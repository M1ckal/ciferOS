import SwiftUI
import CiferKit

struct LaunchView: View {
    @Environment(Computer.self) private var c
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var arrived = false
    @State private var choosing = false
    @State private var sessions = false

    var body: some View {
        ZStack(alignment: .leading) {
            Hero(arrived: arrived)
            LinearGradient(colors: [Ink.night, Ink.night.opacity(0.92), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.62, y: 0.5)).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) {
                    Ring(size: 26)
                    Text("ciferOS").geist(21, 620, tracking: -0.045)
                }
                .padding(.top, 58)
                Spacer(minLength: 20)
                ZStack(alignment: .leading) {
                    if choosing { WayOut(done: begin, back: { withAnimation(.cifer(0.5)) { choosing = false } }).transition(slide(40)) }
                    else if sessions { SessionsView { withAnimation(.cifer(0.5)) { sessions = false } }.transition(slide(40)) }
                    else { words.transition(slide(-40)) }
                }
                Spacer(minLength: 20)
                VStack(alignment: .leading, spacing: 16) { if !choosing, !sessions { reminder.transition(.opacity) }; footer }.padding(.bottom, 40).opacity(choosing ? 0 : 1)
            }
            .padding(.leading, 76)
            .opacity(arrived ? 1 : 0)
            .offset(y: arrived || still ? 0 : 14)
        }
        .onAppear { withAnimation(.cifer(1.1).delay(0.1)) { arrived = true }; c.keeper.count() }
        #if CIFER_DEV
        .onReceive(NotificationCenter.default.publisher(for: .init("dev.sessions"))) { _ in withAnimation(.cifer(0.5)) { sessions = true } }
        #endif
        .onChange(of: c.askRoute) { if c.askRoute { c.askRoute = false; withAnimation(.cifer(0.5)) { choosing = true } } }
    }

    private func slide(_ x: CGFloat) -> AnyTransition { still ? .opacity : .opacity.combined(with: .offset(x: x)) }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A private computer for your Mac").kicker(Ink.sealSoft)
            Heading(["Your Mac forgets.", "Your Vault remembers."], 66).padding(.top, 18)
            Text("A new desktop every time. It has never met you, it reaches the web through Tor, and it is gone when you close it. What matters, you seal.")
                .geist(18, 400, tracking: -0.018).lineSpacing(5).foregroundStyle(Ink.sub).frame(width: 520, alignment: .leading)
                .padding(.top, 24)
            HStack(spacing: 12) {
                Button("Start fresh") { if c.settings.route == nil { withAnimation(.cifer(0.5)) { choosing = true } } else { begin() } }
                    .buttonStyle(SealButton()).keyboardShortcut(.defaultAction)
                SealedButton { withAnimation(.cifer(0.5)) { sessions = true } }
            }
            .padding(.top, 38)
        }
    }

    private func begin() { c.start() }

    @ViewBuilder private var reminder: some View {
        if let age = Upkeep.due(since: Bundle.main.object(forInfoDictionaryKey: "CiferFetched") as? String) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.sealSoft)
                VStack(alignment: .leading, spacing: 3) {
                    Text("This ciferOS is \(age) old").geist(14, 560)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("For the latest fixes, run").geist(14, 400).foregroundStyle(Ink.muted)
                        Text("git pull && ./build.sh update").mono(12.5, 500).foregroundStyle(Ink.sub).textSelection(.enabled)
                        Text("in its folder.").geist(14, 400).foregroundStyle(Ink.muted)
                    }
                }
            }
            .seen("reminder")
        }
    }

    @ViewBuilder private var footer: some View {
        if let way = c.settings.route {
            HStack(spacing: 12) {
                Image(systemName: way.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.sealSoft)
                Text(way.title).geist(14, 560)
                Text(way.promise).geist(14, 400).foregroundStyle(Ink.muted)
                Button("Change") { withAnimation(.cifer(0.5)) { choosing = true } }.buttonStyle(QuietButton(size: 13, height: 30))
            }
        } else {
            Text("Nothing has touched the network yet.").geist(14, 400).foregroundStyle(Ink.muted)
        }
    }
}

/// Large lines set close together, the way CIFER sets them.
struct Heading: View {
    let lines: [String], size: CGFloat
    init(_ lines: [String], _ size: CGFloat) { self.lines = lines; self.size = size }
    var body: some View {
        VStack(alignment: .leading, spacing: -size * 0.27) {
            ForEach(lines, id: \.self) { Text($0).geist(size, 590, tracking: -0.062).fixedSize() }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// The vault's mechanism, taken apart. It drifts, very slowly, and only while ciferOS is in front.
private struct Hero: View {
    var arrived: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var front
    @State private var drifted = 0.0
    @State private var since = Date.now
    private var rests: Bool { still || (front == .inactive && !Dev.allowed) }
    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: rests)) { t in
                let s = rests ? drifted : drifted + max(0, t.date.timeIntervalSince(since))
                Image(nsImage: Files.picture("mechanism.jpg"))
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: max(1080, g.size.width * 0.86))
                    .rotationEffect(.degrees(sin(s / 7) * 0.5))
                    .offset(x: cos(s / 9) * 5, y: sin(s / 5) * 7)
                    .blendMode(.screen)
                    .mask(RadialGradient(colors: [.white, .white, .clear], center: .center, startRadius: 0, endRadius: max(560, g.size.width * 0.44)))
            }
            .position(x: g.size.width * 0.80, y: g.size.height * 0.5)
            .opacity(arrived ? 1 : 0)
            .scaleEffect(arrived || still ? 1 : 1.05)
        }
        .onChange(of: rests) { _, rest in if rest { drifted += Date.now.timeIntervalSince(since) } else { since = .now } }
        .allowsHitTesting(false)
    }
}

extension Settings.Way {
    var title: String { switch self { case .tor: "Tor"; case .bridge: "Tor through a bridge"; case .offline: "Stay offline" } }
    var symbol: String { switch self { case .tor: "point.3.connected.trianglepath.dotted"; case .bridge: "arrow.trianglehead.branch"; case .offline: "airplane" } }
    var promise: String {
        switch self {
        case .tor: "Your network sees that you use Tor, never which sites."
        case .bridge: "Your network has a hard time seeing Tor at all."
        case .offline: "Nothing connects. Files, notes and the Vault folder work."
        }
    }
}

/// The one question before anything touches a network.
struct WayOut: View {
    @Environment(Computer.self) private var c
    /// True when a desktop is already open and only its gateway changes.
    var inside = false
    var done: () -> Void
    var back: () -> Void
    @State private var way: Settings.Way = .tor
    @State private var lines = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(inside ? "This desktop stays open" : "Before anything connects").kicker(Ink.sealSoft)
            if inside { Text("Choose your way out.").geist(38, 590, tracking: -0.055).padding(.top, 10) } else { Heading(["Choose your", "way out."], 58).padding(.top, 16) }
            VStack(spacing: 10) { ForEach(Settings.Way.allCases, id: \.self) { w in option(w) } }.padding(.top, inside ? 22 : 30).frame(width: 540)
            if way == .bridge {
                VStack(alignment: .leading, spacing: 9) {
                    TextEditor(text: $lines).font(Type.font("Geist Mono", 12, 400)).scrollContentBackground(.hidden)
                        .padding(10).frame(height: 78).card(14)
                        .overlay(alignment: .topLeading) {
                            if lines.isEmpty { Text("Paste your bridge lines, one per line").mono(12, 400).foregroundStyle(Ink.muted).padding(16).allowsHitTesting(false) }
                        }
                    Text(problem ?? "Ask for some at bridges.torproject.org, or by email to bridges@torproject.org.")
                        .geist(13, 400).foregroundStyle(problem == nil ? Ink.muted : Ink.sealSoft)
                }
                .frame(width: 540).padding(.top, 12).transition(.opacity.combined(with: .move(edge: .top)))
            }
            Text("In some countries the use of Tor is restricted. You know yours best.").geist(13, 400).foregroundStyle(Ink.muted).padding(.top, 18)
            HStack(spacing: 12) {
                Button(inside ? (way == .offline ? "Go offline" : "Connect") : way == .offline ? "Start offline" : "Connect and start") {
                    c.settings.bridges = parsed
                    c.settings.route = way
                    done()
                }
                .buttonStyle(SealButton()).keyboardShortcut(.defaultAction).disabled(way == .bridge && (parsed.isEmpty || problem != nil))
                Button(inside ? "Cancel" : "Back", action: back).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
            }
            .padding(.top, 26)
        }
        .onAppear { way = c.settings.route ?? .tor; lines = c.settings.bridges.joined(separator: "\n") }
    }

    private var parsed: [String] { Bridges.read(lines).lines }
    private var problem: String? { Bridges.read(lines).strange.map { "This does not look like a bridge line: \($0.prefix(38))…" } }

    private func option(_ w: Settings.Way) -> some View {
        Button { withAnimation(.cifer(0.35)) { way = w } } label: {
            HStack(spacing: 16) {
                Image(systemName: w.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(way == w ? Ink.seal : Ink.sub).frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(w.title).geist(16.5, 590, tracking: -0.02)
                    Text(w.promise).geist(14, 400).foregroundStyle(Ink.sub)
                }
                Spacer()
                Circle().strokeBorder(way == w ? Ink.seal : Ink.line(0.25), lineWidth: way == w ? 6 : 1.5).frame(width: 20, height: 20)
            }
            .padding(.horizontal, 18).frame(height: 72)
            .card(18, fill: .white.opacity(way == w ? 0.075 : 0.03))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(way == w ? Ink.seal.opacity(0.75) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(way == w ? .isSelected : [])
    }
}

/// Three arcs: the gateway, the desktop and Tor. The numbers are measured, not staged.
struct BootView: View {
    @Environment(Computer.self) private var c
    var body: some View {
        VStack(spacing: 46) {
            ZStack {
                RadialGradient(stops: [.init(color: Ink.seal.opacity(0.17), location: 0), .init(color: Ink.seal.opacity(0.055), location: 0.42), .init(color: .clear, location: 1)], center: .center, startRadius: 0, endRadius: 420).frame(width: 840, height: 840)
                Ring(size: 148, a: c.gatewayAt != nil || c.settings.route == .offline ? 1 : 0.12, b: c.desktopAt != nil ? 1 : 0.2, c: torPart, track: 0.08)
            }
            .frame(height: 170)
            if let w = c.keeper.work {
                VStack(spacing: 20) {
                    Text(Self.words(w)).geist(20, 540, tracking: -0.03).contentTransition(.numericText())
                    if w == .waiting { Button("Open the desktop without it") { c.stopWaiting() }.buttonStyle(QuietButton(size: 14, height: 38)) }
                }
                .frame(height: 50, alignment: .top)
            } else {
            HStack(spacing: 56) {
                part("Gateway", c.settings.route == .offline ? "off" : c.gatewayAt.map(seconds) ?? "starting")
                part("Desktop", c.desktopAt.map(seconds) ?? "starting")
                part("Tor", tor)
            }
            .frame(height: 50)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private static func words(_ w: Keeper.Work) -> String {
        switch w { case .waiting: "Waiting for Tor, to reach CIFER Vault"; case .fetching(let p): "Fetching your session, \(Int(p * 100)) %"; default: "Opening your session" }
    }
    private var torPart: Double {
        switch c.line { case .connecting(let p, _): max(0.04, Double(p) / 100); case .connected: 1; default: 0 }
    }
    private var tor: String {
        switch c.line { case .connecting(let p, _): "\(p) %"; case .connected: c.torAt.map(seconds) ?? "ready"; case .offline: c.settings.route == .offline ? "off" : "waiting"; default: "stopped" }
    }
    private func seconds(_ s: Double) -> String { String(format: "%.1f s", s) }
    private func part(_ name: String, _ value: String) -> some View {
        VStack(spacing: 8) {
            Text(name).kicker()
            Text(value).geist(20, 540, tracking: -0.03).monospacedDigit().contentTransition(.numericText()).foregroundStyle(value == "off" ? Ink.muted : Ink.paper)
        }
        .frame(width: 110)
    }
}

struct GoneView: View {
    @Environment(Computer.self) private var c
    @State private var shown = false
    var body: some View {
        VStack(spacing: 0) {
            Ring(size: 54, a: shown ? 0 : 1, b: shown ? 0 : 1, c: shown ? 0 : 1, track: 0.09)
            Text("Gone.").geist(84, 590, tracking: -0.065).padding(.top, 30)
            VStack(spacing: 5) {
                Text("That desktop no longer exists." + (rest?.line ?? "")).seen(rest?.name)
                if c.crossing.saved { Text("What you saved to your Mac stays there, and it is not locked.").seen("unlocked") }
            }
            .geist(18, 400, tracking: -0.018).foregroundStyle(Ink.sub).padding(.top, 14)
            HStack(spacing: 12) {
                Button("Start again") { c.again() }.buttonStyle(SealButton()).keyboardShortcut(.defaultAction)
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(QuietButton())
            }
            .padding(.top, 38)
            if c.left != .nothing, !c.keeper.wordsWritten, c.keeper.phrase != nil {
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("One thing left: your twelve words").geist(15.5, 580, tracking: -0.025)
                        Text("If this Mac is lost, they are the only way back in.").geist(13.5, 400).foregroundStyle(Ink.sub)
                    }
                    Button("Show them") { withAnimation(.cifer()) { c.keeper.sheet = .words } }.buttonStyle(QuietButton(size: 14, height: 38))
                }
                .padding(.leading, 20).padding(.trailing, 14).padding(.vertical, 14).card(20).padding(.top, 44).seen("unwritten")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { withAnimation(.cifer(1.6).delay(0.25)) { shown = true } }
    }
    /// It says that nothing was saved only when that is true.
    private var rest: (line: String, name: String)? {
        switch c.left {
        case .sealed: (" What you sealed is safe, and only you can open it.", "sealed")
        case .earlier: (" Your session is still there, as you last sealed it.", "earlier")
        case .nothing: c.crossing.saved ? nil : (" Nothing of it was saved.", "nothing")
        }
    }
}

struct BrokenView: View {
    @Environment(Computer.self) private var c
    let why: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Ring(size: 40, color: Ink.muted)
            Text("That did not work.").geist(54, 590, tracking: -0.06).padding(.top, 26)
            Text(why).geist(17, 400).lineSpacing(4).foregroundStyle(Ink.sub).frame(width: 520, alignment: .leading).padding(.top, 14).textSelection(.enabled)
            Button("Back") { c.again() }.buttonStyle(SealButton()).padding(.top, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The same question again, over an open desktop.
struct WaySheet: View {
    @Environment(Computer.self) private var c
    var body: some View {
        ZStack {
            Ink.night.opacity(0.74).contentShape(Rectangle()).onTapGesture { close() }
            WayOut(inside: true, done: { c.reconnect() }, back: close).padding(34).modal()
        }
    }
    private func close() { withAnimation(.cifer(0.35)) { c.choosingWay = false } }
}

/// The network does not work, and only the person can decide what to do about it.
struct TroubleCard: View {
    @Environment(Computer.self) private var c
    let trouble: Computer.Trouble
    var body: some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: "network.slash").font(.system(size: 18, weight: .medium)).foregroundStyle(Ink.sealSoft).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(trouble == .blocked ? "Tor is not getting through." : "Not connected.").geist(16.5, 590, tracking: -0.025)
                Text(detail).geist(14, 400).foregroundStyle(Ink.sub).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if trouble == .blocked {
                        Button("Use a bridge") { withAnimation(.cifer()) { c.choosingWay = true } }.buttonStyle(SealButton(size: 14, height: 38))
                        Button("Keep trying") { c.hush() }.buttonStyle(QuietButton(size: 14, height: 38))
                    } else {
                        Button("Reconnect") { c.reconnect() }.buttonStyle(SealButton(size: 14, height: 38))
                        Button("Another way") { withAnimation(.cifer()) { c.choosingWay = true } }.buttonStyle(QuietButton(size: 14, height: 38))
                        Button("Not now") { c.hush() }.buttonStyle(QuietButton(size: 14, height: 38))
                    }
                }
                .padding(.top, 11)
            }
        }
        .padding(.leading, 20).padding(.trailing, 24).padding(.vertical, 19)
        .frame(width: 480, alignment: .leading).modal()
    }
    private var detail: String {
        switch trouble {
        case .blocked: "This network may be blocking it. A bridge hides that you use Tor. Nothing in this desktop is lost."
        case .stopped(let why): why
        }
    }
}
