import SwiftUI
import CiferKit

/// Everything a side panel shares: glass, a heading, a way to close it.
struct PanelFrame<Content: View>: View {
    @Environment(Computer.self) private var c
    let kicker: String, title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(kicker).kicker()
                    Text(title).geist(30, 590, tracking: -0.05)
                }
                Spacer()
                Button { withAnimation(.cifer(0.35)) { c.panel = nil } } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28).background(Circle().fill(.white.opacity(0.07))) }
                    .buttonStyle(.plain).foregroundStyle(Ink.sub).accessibilityLabel("Close")
            }
            .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 16)
            ScrollView(showsIndicators: false) { VStack(alignment: .leading, spacing: 14) { content }.padding(.horizontal, 16).padding(.bottom, 18) }
        }
        .smoked(24, 0.66)
        .shadow(color: .black.opacity(0.55), radius: 40, y: 18)
    }
}

struct ProofPanel: View {
    @Environment(Computer.self) private var c
    var body: some View {
        PanelFrame(kicker: "See for yourself", title: "Proof") {
            route
            if let h = c.hardware { facts(h) }
            leaks
            line
        }
    }

    private var route: some View {
        VStack(alignment: .leading, spacing: 0) {
            RouteMap(codes: c.line == .connected ? c.route.compactMap(\.country) : []).frame(height: 142).padding(.top, 6)
            VStack(alignment: .leading, spacing: 5) {
                Text(heading).geist(16, 580, tracking: -0.025).fixedSize(horizontal: false, vertical: true)
                Text(detail).geist(13.5, 400).foregroundStyle(Ink.sub).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 14)
            if c.line == .connected {
                Button { c.newIdentity() } label: { Label("New identity", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity) }
                    .buttonStyle(QuietButton(size: 14, height: 38)).padding(.horizontal, 12).padding(.bottom, 12)
            } else if c.line != .cut {
                Button { withAnimation(.cifer()) { c.choosingWay = true } } label: { Label(c.line == .offline ? "Go online" : "Another way", systemImage: "arrow.trianglehead.branch").frame(maxWidth: .infinity) }
                    .buttonStyle(QuietButton(size: 14, height: 38)).padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .card()
    }
    private var heading: String {
        switch c.line {
        case .connected: c.route.isEmpty ? "Connected through Tor." : c.route.map { $0.country.map(Amount.country) ?? $0.nickname }.joined(separator: " → ")
        case .connecting(let p, let what): "\(what), \(p) %"
        case .offline: "Offline. Nothing connects."
        case .cut: "The line is cut."
        case .failed(let why): why
        }
    }
    private var detail: String {
        switch c.line {
        case .connected: "One of the paths in use. Each site gets its own, and no single relay knows both you and the site."
        case .connecting: "Nothing in the desktop can leave until Tor is ready."
        case .offline: "There is no gateway, so there is no way out to block."
        case .cut: "Every wire was closed on the Mac. The desktop cannot open a new one."
        case .failed: "The desktop has no other way out, so nothing leaked."
        }
    }

    private func facts(_ h: Hardware) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [.init(.flexible(), spacing: 8), .init(.flexible(), spacing: 8), .init(.flexible())], spacing: 8) {
                fact(h.networkCards, "network cards"); fact(h.writableDisks, "writable disks"); fact(h.sharedFolders, "shared folders")
                fact(h.microphones, "microphones"); fact(h.cameras, "cameras"); fact(h.clipboards, "clipboard links")
            }
            Text("Counted from the machine's own configuration, as Apple's hypervisor runs it.").geist(12.5, 400).foregroundStyle(Ink.muted).padding(.horizontal, 4)
        }
    }
    private func fact(_ n: Int, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(n)").geist(30, 560, tracking: -0.05).foregroundStyle(n == 0 ? Ink.paper : Ink.sealSoft)
            Text(what).geist(12.5, 400).foregroundStyle(Ink.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 10).card(14)
        .accessibilityElement(children: .combine)
    }

    private var leaks: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Leak test").geist(16, 580, tracking: -0.025)
                    Text("Tries to get out, from the inside.").geist(13.5, 400).foregroundStyle(Ink.sub)
                }
                Spacer()
                Button(c.testing ? "Trying" : c.checks.isEmpty ? "Run" : "Again") { c.leakTest() }.buttonStyle(QuietButton(size: 14, height: 34)).disabled(c.testing)
            }
            ForEach(c.checks) { k in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: k.ok ? "checkmark" : "exclamationmark.triangle.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(k.ok ? Ink.sealSoft : .red).frame(width: 14)
                    Text(k.text).geist(13.5, 440).foregroundStyle(k.ok ? Ink.lead : Ink.paper).fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .padding(16).card()
    }

    private var line: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Traffic").geist(16, 580, tracking: -0.025)
                Spacer()
                Text("\(Amount.bytes(Int(c.traffic.down))) in, \(Amount.bytes(Int(c.traffic.up))) out").geist(13, 400).foregroundStyle(Ink.sub)
            }
            Spark(values: c.history).frame(height: 44)
            Text("Counted by the Mac, never recorded and never read.").geist(12.5, 400).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            if c.line != .offline {
                Toggle(isOn: Binding(get: { c.line == .cut }, set: { _ in c.toggleCut() })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cut the line").geist(14.5, 560)
                        Text("Closes every wire at once.").geist(12.5, 400).foregroundStyle(Ink.sub)
                    }
                }
                .toggleStyle(SealSwitch()).padding(.top, 4)
            }
        }
        .padding(16).card()
    }
}

struct Spark: View {
    let values: [Double]
    var body: some View {
        Canvas { g, s in
            let top = max(4000, values.max() ?? 1), n = values.count, w = s.width / CGFloat(n)
            for (i, v) in values.enumerated() {
                let h = v <= 0 ? 1.5 : max(2.5, s.height * sqrt(v / top))
                let r = CGRect(x: CGFloat(i) * w, y: s.height - h, width: max(1.5, w - 2), height: h)
                g.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(v <= 0 ? Ink.line(0.12) : Ink.seal.opacity(0.35 + 0.65 * Double(i) / Double(n))))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The world in dots, and the way through it.
struct RouteMap: View {
    let codes: [String]
    @State private var drawn = 0.0
    var body: some View {
        MapCanvas(codes: codes, drawn: drawn)
            .onChange(of: codes, initial: true) { drawn = 0; withAnimation(.cifer(1.3)) { drawn = 1 } }
            .accessibilityHidden(true)
    }
}

private struct MapCanvas: View, Animatable {
    let codes: [String]
    var drawn: Double
    var animatableData: Double { get { drawn } set { drawn = newValue } }
    @Environment(\.accessibilityReduceMotion) private var still

    private static let land: [CGPoint] = {
        var out: [CGPoint] = []
        for (y, row) in MapData.rows.enumerated() {
            for (i, ch) in row.enumerated() {
                let v: Int = ch.hexDigitValue ?? 0
                for b in 0..<4 where v & (8 >> b) != 0 { out.append(CGPoint(x: i * 4 + b, y: y)) }
            }
        }
        return out
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || codes.isEmpty)) { t in
            let now = t.date.timeIntervalSinceReferenceDate
            Canvas { (g: inout GraphicsContext, size: CGSize) in draw(&g, size, now) }
        }
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ now: Double) {
        let cell = min(size.width / CGFloat(MapData.columns), size.height / CGFloat(MapData.rows.count))
        let left = (size.width - cell * CGFloat(MapData.columns)) / 2, dot = cell * 0.62
        var dots = Path()
        for d in Self.land { dots.addEllipse(in: CGRect(x: left + d.x * cell, y: d.y * cell, width: dot, height: dot)) }
        g.fill(dots, with: .color(.white.opacity(0.17)))
        var points: [CGPoint] = []
        for code in codes {
            guard let p = MapData.places[code] else { continue }
            let column = CGFloat((p.lon - MapData.west) / MapData.step), row = CGFloat((MapData.north - p.lat) / MapData.step)
            points.append(CGPoint(x: left + column * cell, y: row * cell))
        }
        for (a, b) in zip(points, points.dropFirst()) where a != b {
            let d = hypot(b.x - a.x, b.y - a.y)
            var arc = Path()
            arc.move(to: a)
            arc.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - max(9, d * 0.32)))
            g.stroke(arc.trimmedPath(from: 0, to: drawn), with: .color(Ink.seal.opacity(0.75)), lineWidth: 1.3)
            if drawn >= 1, !still, let p = arc.trimmedPath(from: 0, to: max(0.001, (now * 0.55).truncatingRemainder(dividingBy: 1))).currentPoint {
                g.fill(Path(ellipseIn: CGRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6)), with: .color(Ink.paper))
            }
        }
        for p in points {
            let big = 6 + 3 * (still ? 0.5 : (sin(now * 2.4) + 1) / 2)
            g.fill(Path(ellipseIn: CGRect(x: p.x - big, y: p.y - big, width: big * 2, height: big * 2)), with: .color(Ink.seal.opacity(0.20)))
            g.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Ink.seal))
        }
    }
}
