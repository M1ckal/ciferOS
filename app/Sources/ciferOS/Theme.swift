import SwiftUI
import CoreText

/// CIFER's colours. Night surfaces, paper text, one orange.
enum Ink {
    static let night = hex(0x050506), paper = hex(0xfaf9f7), seal = hex(0xff5a25), sealBright = hex(0xff672f), sealSoft = hex(0xff8a58)
    static let focus = hex(0xff9368), onSeal = hex(0x190a03), sub = hex(0xb6b5b7), muted = hex(0x99999f), lead = hex(0xcbcad0)
    static let surface = hex(0x111113), card = hex(0x151516), surface2 = hex(0x17171a), selected = hex(0x2a2a2c)
    static func line(_ a: Double = 0.125) -> Color { .white.opacity(a) }
    private static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

/// Geist and Geist Mono at any weight, not only the named ones.
enum Type {
    @MainActor private static var cache: [String: Font] = [:]
    static func register() {
        for name in ["Geist", "GeistMono"] {
            if let url = Files.resource("Fonts/\(name).ttf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
    }
    @MainActor static func font(_ family: String, _ size: CGFloat, _ weight: CGFloat) -> Font {
        let key = "\(family) \(size) \(weight)"
        if let f = cache[key] { return f }
        let d = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [0x77676874 /* wght */: weight],
        ] as CFDictionary)
        let f = Font(CTFontCreateWithFontDescriptor(d, size, nil))
        cache[key] = f
        return f
    }
}

extension View {
    @MainActor func geist(_ size: CGFloat, _ weight: CGFloat = 400, tracking: CGFloat = -0.012) -> some View {
        font(Type.font("Geist", size, weight)).tracking(size * tracking)
    }
    @MainActor func mono(_ size: CGFloat, _ weight: CGFloat = 500, tracking: CGFloat = 0) -> some View {
        font(Type.font("Geist Mono", size, weight)).tracking(size * tracking)
    }
    /// The small capitals above a heading.
    @MainActor func kicker(_ color: Color = Ink.muted) -> some View {
        mono(11, 500, tracking: 0.105).textCase(.uppercase).foregroundStyle(color)
    }
    func card(_ radius: CGFloat = 18, fill: Color = Color.white.opacity(0.045)) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Ink.line(0.10)))
    }
}

/// Smoked glass. Apple's own glass turns grey when the window is not in front, and text on it gets hard to read.
private struct Smoke: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.blendingMode = .withinWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

extension View {
    func smoked(_ radius: CGFloat, _ dark: Double, edge: Double = 0.13) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background { ZStack { Smoke(); Ink.night.opacity(dark) }.clipShape(shape) }
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(edge * 1.7), .white.opacity(edge * 0.55)], startPoint: .top, endPoint: .bottom)).allowsHitTesting(false))
    }
    /// The card of a question that has to be answered. Solid: nothing shows through behind twelve words.
    func modal() -> some View {
        background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(LinearGradient(colors: [Ink.surface2, Ink.surface], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Ink.line(0.13)))
            .shadow(color: .black.opacity(0.6), radius: 60, y: 30)
    }
}

extension Animation {
    /// The brand's one curve.
    static func cifer(_ seconds: Double = 0.5) -> Animation { .timingCurve(0.2, 0.7, 0.25, 1, duration: seconds) }
}

/// The logo: a key split in three parts. Each part can be partly drawn, which is how things load here.
struct RingShape: Shape {
    var parts: AnimatablePair<Double, AnimatablePair<Double, Double>>
    init(_ a: Double = 1, _ b: Double = 1, _ c: Double = 1) { parts = .init(a, .init(b, c)) }
    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> { get { parts } set { parts = newValue } }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let s = min(rect.width, rect.height), r = s * 15 / 40, c = CGPoint(x: rect.midX, y: rect.midY)
        for (i, v) in [parts.first, parts.second.first, parts.second.second].enumerated() where v > 0.001 {
            let from = Double(i) * 120 - 60
            p.move(to: CGPoint(x: c.x + r * cos(from * .pi / 180), y: c.y + r * sin(from * .pi / 180)))
            p.addArc(center: c, radius: r, startAngle: .degrees(from), endAngle: .degrees(from + 92 * min(1, v)), clockwise: false)
        }
        return p
    }
}

struct Ring: View {
    var size: CGFloat
    var a = 1.0, b = 1.0, c = 1.0
    var color = Ink.seal
    var track = 0.0
    var body: some View {
        ZStack {
            if track > 0 { RingShape().stroke(Ink.line(track), lineWidth: size * 8.5 / 40) }
            RingShape(a, b, c).stroke(color, lineWidth: size * 8.5 / 40)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The one orange action on a screen.
struct SealButton: ButtonStyle {
    var size: CGFloat = 16
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .geist(size, 600)
            .foregroundStyle(Ink.onSeal)
            .padding(.horizontal, height * 0.52)
            .frame(height: height)
            .background(Capsule().fill(over ? Ink.sealBright : Ink.seal))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center)))
            .shadow(color: Ink.seal.opacity(over ? 0.45 : 0.28), radius: over ? 26 : 18, y: 6)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.cifer(0.25), value: over).animation(.cifer(0.15), value: configuration.isPressed)
            .onHover { over = $0 }
            .contentShape(Capsule())
    }
}

struct QuietButton: ButtonStyle {
    var size: CGFloat = 16
    var height: CGFloat = 52
    var tint = Ink.paper
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .geist(size, 540)
            .foregroundStyle(tint)
            .padding(.horizontal, height * 0.46)
            .frame(height: height)
            .background(Capsule().fill(.white.opacity(over ? 0.11 : 0.055)))
            .overlay(Capsule().strokeBorder(Ink.line(over ? 0.28 : 0.15)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.cifer(0.25), value: over).animation(.cifer(0.15), value: configuration.isPressed)
            .onHover { over = $0 }
            .contentShape(Capsule())
    }
}

/// A square button of the top bar.
struct BarButton: ButtonStyle {
    var on = false
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .geist(12.5, 520)
            .foregroundStyle(on ? Ink.sealSoft : over ? Ink.paper : Ink.sub)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(configuration.isPressed ? 0.16 : on ? 0.10 : over ? 0.08 : 0)))
            .contentShape(Rectangle())
            .animation(.cifer(0.2), value: over)
            .onHover { over = $0 }
    }
}

/// A switch with the brand's shape and colour.
struct SealSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 14) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                Capsule().fill(configuration.isOn ? Ink.seal : .white.opacity(0.13)).frame(width: 40, height: 24)
                    .overlay(Circle().fill(configuration.isOn ? Ink.onSeal : Ink.sub).padding(4).frame(maxWidth: .infinity, alignment: configuration.isOn ? .trailing : .leading))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.cifer(0.28), value: configuration.isOn)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

enum Files {
    /// The app carries everything it needs. While developing, CIFEROS_RES points at the same layout.
    static let root: URL = {
        if let dev = ProcessInfo.processInfo.environment["CIFEROS_RES"], Dev.allowed { return URL(fileURLWithPath: dev) }
        return Bundle.main.resourceURL!
    }()
    static func resource(_ path: String) -> URL? {
        let u = root.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    @MainActor private static var pictures: [String: NSImage] = [:]
    @MainActor static func picture(_ name: String) -> NSImage {
        if let p = pictures[name] { return p }
        let p = resource("Pictures/" + name).flatMap { NSImage(contentsOf: $0) } ?? NSImage()
        pictures[name] = p
        return p
    }
}
